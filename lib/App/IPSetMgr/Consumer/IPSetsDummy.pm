#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## This is a wrapper around the IPSets consumer to allow testing
## The aim is to subclass the few methods that call ipsets and
## just log in the parent
##
 
package App::IPSetMgr::Consumer::IPSetsDummy;

$App::IPSetMgr::Consumer::IPSetsDummy::VERSION = '1.0';

use App::IPSetMgr::Consumer::IPSets;
use base qw(App::IPSetMgr::Consumer::IPSets);

#################################################################
#################################################################

sub
_simple_set_cmd
{
    my $self = shift;
    my $cmd = shift;
    $self->print( "_simple_set_cmd: $cmd\n" )
        if ! $self->verbose;
}

sub
_start
{
    my $self = shift;
    my $bulk = shift || 0;

    my $cmd = $bulk ? '|ipset restore' : '|ipset - >/dev/null';

    $self->print( "_start: _fh handle to run ", $cmd, "\n" );
}

sub
_apply_to_set
{
    my $self = shift;
    my $setname = shift;

    my ($v,$l,$ip);

    $v = $self->verbose;

    foreach $ip( @{$_[0]} )
    {
        $ip = $ip->{'ip_orig'}
            if ref($ip);
        $l = "_apply_to_set: add $setname $ip -exist";
        $self->print( $l )
            if ! $v;
    }
    return 1;
}

sub
_finish_core
{
    my $self = shift;
    $self->print( "_finish_core:\n" );
    return;
}


#################################################################
#################################################################

sub
live_entry
{
    my $self = shift;

    $self->_apply_to_set( @_ );

}

1;

#################################################################
#################################################################

__END__

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
