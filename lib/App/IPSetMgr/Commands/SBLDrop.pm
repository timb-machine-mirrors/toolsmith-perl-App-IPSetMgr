#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for SBLDrop
##
## Spamhaus maintains a free pair of lists for CIDR to drop
## traffic from.
##
## https://www.spamhaus.org/blocklists/do-not-route-or-peer/
##
## The cleanest mechanism would be to utilise the ASN set, but
## the current ASN source misses many ASN.
##
## Instead we will use the IPV4/IPV6 CIDR lists.
##
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::SBLDrop;

$App::IPSetMgr::Commands::SBLDrop::VERSION = '1.0';

use App::IPSetMgr::Commands::base_fileload_for_set;
use base qw(App::IPSetMgr::Commands::base_fileload_for_set);

use App::IPSetMgr::Util::IP;

#################################################################
#################################################################


sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {

            '_json'     => JSON->new,

            }
	    );

    $self->_json->relaxed(1);

    # And install command handler
    $self->main->add_command_handlers( $self,
        {
            'sblload'	=> 'sblload',
        } );

    return $self;
}



#################################################################
#################################################################
##
##
## bulkload a SBLDrop file.
## format of file is assumed to be lines of JSON objects
## two line formats
##
## {"cidr":"2a0b:f500::/29","sblid":"SBL366505","rir":"ripencc"}
## {"cidr":"223.254.0.0/16","sblid":"SBL212803","rir":"apnic"}
##
## or
##
## {"type":"metadata","timestamp":1749125274,"size":92565,"records":1525,"copyright":"(c) 2025 The Spamhaus Project SLU","terms":"https://www.spamhaus.org/drop/terms/"}
##


sub
parse_line
{
    my $self = shift;
    my $line = shift;

    my ($j,$ip,$l,$comment);

    $j = $self->_json->decode( $line );

    if ( ! $j || ! exists $j->{'cidr'} )
    {
	    return undef;
    }
    $ip = $j->{'cidr'};

    if ( ! ( $l = App::IPSetMgr::Util::IP->new( $ip ) ) )
    {
        print STDERR "Ignoring <$ip> ". $App::IPSetMgr::Util::IP::Error. "\n";
        return undef;
    }

    # Should now have everything
    return  ( $l, $j->{'sblid'} );
}


sub
validate_params
{
    my $self = shift;
    
    # Set source if not provided
    $self->source( 'sbldrop' )
	    if ! defined $self->source;
        
    return $self->SUPER::validate_params;
}

 
sub
sblload
{
    my $self = shift;
    
    $self->validate_params;

    # remove old entries from this source
    $self->_set->flush_set_source( $self->source )
        if defined $self->source;

    $self->load( @_ );

    return 0;
}


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Commands::SBLLoad> - Bulk load queue data

=head1 SYNOPSIS

This module handles loading of IP data.

=head2 sblload

The sblload routine loads a given SBL Drop file which contains
lines containing json objects with CIDR.

=head1 VERSION

version 1.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
