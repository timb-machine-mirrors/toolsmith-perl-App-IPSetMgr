#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for ASN specifics
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::base_fileload_for_set;

$App::IPSetMgr::Commands::base_fileload_for_set::VERSION = '1.0';

use App::IPSetMgr::Commands::base_fileload;
use base qw(App::IPSetMgr::Commands::base_fileload);

use App::IPSetMgr::Util::IP;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {},
                @_,

                '_set'   => undef,
            );

    return $self;
}


#################################################################
#################################################################
##
##

sub
parse_line
{
    my $self = shift;
    my $line = shift;

    my (@b,$ip);

    @b = split /\s+/, $line;
    return 0
        if ! ( $ip = App::IPSetMgr::Util::IP->new( $b[0] ) );
  
    return ($ip,'');
}


sub
load_line
{
    # Full override
    my $self = shift;
    my $line = shift;

    my ($ip,$comment) = $self->parse_line( $line );
    return 0
        if ! $ip;

    # Should now have everything
    return $self->_set->add_ip_entries( $comment, $self->source || '', $ip );
}


sub
validate_params
{
    my $self = shift;
    
    $self->_set( $self->require_valid_setname );
    
    return $self->SUPER::validate_params;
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

B<App::IPSetMgr::Commands::BulkLoad> - Bulk load queue data

=head1 SYNOPSIS

This module handles loading of IP data.

=head2 bulkload

The bulkload routine loads a given file which contains lines
containing either plain IP/cidr or ipset save data.

=head1 VERSION

version 1.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
